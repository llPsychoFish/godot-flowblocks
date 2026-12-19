extends GutTest

const BlockScriptSerializationScript = preload("res://addons/block_code/serialization/block_script_serialization.gd")
const ManagedFunctionBaseline = preload("res://addons/block_code/script_coexistence/managed_function_baseline.gd")
const ScriptSyncChangeDetector = preload("res://addons/block_code/script_sync/script_sync_change_detector.gd")
const ScriptInheritancePlanner = preload("res://addons/block_code/script_coexistence/script_inheritance_planner.gd")


func _make_block_script_with_baselines(
	source: String,
	managed_function_names: Array = [],
	managed_hook_names: Array = [],
) -> BlockScriptSerializationScript:
	var block_script := BlockScriptSerializationScript.new()
	block_script.generated_script = source
	block_script.managed_function_baselines = ScriptSyncChangeDetector.extract_baselines(
		source,
		managed_function_names,
		managed_hook_names,
	)
	return block_script


func _make_hook_source(hook_name: String, body_lines: Array) -> String:
	var lines := ["func %s() -> void:" % hook_name]
	for line in body_lines:
		lines.append("\t" + line)
	return "\n".join(lines)


func test_managed_function_baseline_creation_and_duplication() -> void:
	var baseline := ManagedFunctionBaseline.new("my_func", "method:my_func", "func my_func():\n\tpass\n", "abc123", 0)
	assert_eq(baseline.function_name, "my_func")
	assert_eq(baseline.section_id, "method:my_func")
	assert_eq(baseline.source, "func my_func():\n\tpass\n")
	assert_eq(baseline.body_hash, "abc123")
	assert_eq(baseline.order, 0)

	var duplicate := baseline.duplicate_baseline()
	assert_eq(duplicate.function_name, baseline.function_name)
	assert_eq(duplicate.source, baseline.source)
	assert_eq(duplicate.body_hash, baseline.body_hash)
	assert_ne(duplicate.get_instance_id(), baseline.get_instance_id())


func test_extract_baselines_from_source() -> void:
	var source := "\n".join([
		"extends Node",
		"",
		"func _flowblocks_on_ready() -> void:",
		"\tprint('ready')",
		"",
		"func custom_method() -> void:",
		"\tvar value = 5",
	])
	var baselines := ScriptSyncChangeDetector.extract_baselines(source, ["custom_method"], ["_flowblocks_on_ready"])
	assert_eq(baselines.size(), 2)

	var ready_baseline: ManagedFunctionBaseline = baselines[0]
	assert_eq(ready_baseline.function_name, "_flowblocks_on_ready")
	assert_eq(ready_baseline.section_id, "hook:_flowblocks_on_ready")

	var custom_baseline: ManagedFunctionBaseline = baselines[1]
	assert_eq(custom_baseline.function_name, "custom_method")
	assert_eq(custom_baseline.section_id, "method:custom_method")


func test_detect_changes_no_changes() -> void:
	var source := "\n".join([
		"func _flowblocks_on_ready() -> void:",
		"\tprint('ready')",
	])
	var block_script := _make_block_script_with_baselines(source, [], ["_flowblocks_on_ready"])

	var changes := ScriptSyncChangeDetector.detect_changes(source, block_script, [], ["_flowblocks_on_ready"])
	assert_false(changes["changes_detected"])
	assert_eq(changes["summary"]["unchanged_count"], 1)
	assert_eq(changes["summary"]["changed_count"], 0)
	assert_eq(changes["summary"]["new_count"], 0)
	assert_eq(changes["summary"]["removed_count"], 0)


func test_detect_changes_external_edit_to_one_hook() -> void:
	var old_source := "\n".join([
		"func _flowblocks_on_ready() -> void:",
		"\tprint('ready')",
		"func _flowblocks_on_process(delta) -> void:",
		"\tprint('process')",
	])
	var block_script := _make_block_script_with_baselines(old_source, [], ["_flowblocks_on_ready", "_flowblocks_on_process"])

	# User externally edits _flowblocks_on_ready only.
	var new_source := "\n".join([
		"func _flowblocks_on_ready() -> void:",
		"\tprint('externally edited')",
		"func _flowblocks_on_process(delta) -> void:",
		"\tprint('process')",
	])
	var changes := ScriptSyncChangeDetector.detect_changes(new_source, block_script, [], ["_flowblocks_on_ready", "_flowblocks_on_process"])

	assert_true(changes["changes_detected"])
	assert_eq(changes["summary"]["changed_count"], 1)
	assert_eq(changes["summary"]["unchanged_count"], 1)
	assert_eq(changes["summary"]["new_count"], 0)
	assert_eq(changes["summary"]["removed_count"], 0)

	# Compare against the baseline extracted from old_source (the splitter may
	# include a trailing newline when a function is followed by another).
	var old_baselines := ScriptSyncChangeDetector.extract_baselines(
		old_source, [], ["_flowblocks_on_ready", "_flowblocks_on_process"]
	)
	var ready_baseline := ""
	for b in old_baselines:
		if str(b.function_name) == "_flowblocks_on_ready":
			ready_baseline = str(b.source)
			break
	var ready = changes["functions"]["_flowblocks_on_ready"]
	assert_eq(ready["status"], ScriptSyncChangeDetector.STATUS_CHANGED)
	assert_eq(ready["baseline_source"], ready_baseline)
	# current_source includes a trailing newline because ready is followed by
	# process in new_source.
	var new_baselines := ScriptSyncChangeDetector.extract_baselines(
		new_source, [], ["_flowblocks_on_ready", "_flowblocks_on_process"]
	)
	var ready_current := ""
	for b in new_baselines:
		if str(b.function_name) == "_flowblocks_on_ready":
			ready_current = str(b.source)
			break
	assert_eq(ready["current_source"], ready_current)

	var process = changes["functions"]["_flowblocks_on_process"]
	assert_eq(process["status"], ScriptSyncChangeDetector.STATUS_UNCHANGED)


func test_detect_changes_new_function() -> void:
	var old_source := "\n".join([
		"func _flowblocks_on_ready() -> void:",
		"\tprint('ready')",
	])
	var block_script := _make_block_script_with_baselines(old_source, ["new_method"], ["_flowblocks_on_ready"])

	var new_source := "\n".join([
		"func _flowblocks_on_ready() -> void:",
		"\tprint('ready')",
		"func new_method() -> void:",
		"\tpass",
	])
	var changes := ScriptSyncChangeDetector.detect_changes(new_source, block_script, ["new_method"], ["_flowblocks_on_ready"])

	assert_true(changes["changes_detected"])
	assert_eq(changes["summary"]["new_count"], 1)
	assert_eq(changes["summary"]["unchanged_count"], 1)

	var new_func = changes["functions"]["new_method"]
	assert_eq(new_func["status"], ScriptSyncChangeDetector.STATUS_NEW)
	assert_eq(new_func["baseline_source"], "")


func test_detect_changes_removed_function() -> void:
	var old_source := "\n".join([
		"func _flowblocks_on_ready() -> void:",
		"\tprint('ready')",
		"func removed_method() -> void:",
		"\tpass",
	])
	var block_script := _make_block_script_with_baselines(old_source, ["removed_method"], ["_flowblocks_on_ready"])

	# User removed the function from the saved script.
	var new_source := "\n".join([
		"func _flowblocks_on_ready() -> void:",
		"\tprint('ready')",
	])
	var changes := ScriptSyncChangeDetector.detect_changes(new_source, block_script, ["removed_method"], ["_flowblocks_on_ready"])

	assert_true(changes["changes_detected"])
	assert_eq(changes["summary"]["removed_count"], 1)

	var removed = changes["functions"]["removed_method"]
	assert_eq(removed["status"], ScriptSyncChangeDetector.STATUS_REMOVED)
	assert_eq(removed["current_source"], "")


func test_detect_changes_function_specific_not_whole_script() -> void:
	var old_source := "\n".join([
		"func _flowblocks_on_ready() -> void:",
		"\tprint('ready')",
		"func _flowblocks_on_physics_process(delta) -> void:",
		"\tmove_and_slide()",
		"func untouched_method() -> void:",
		"\tpass",
	])
	var block_script := _make_block_script_with_baselines(old_source, ["untouched_method"], ["_flowblocks_on_ready", "_flowblocks_on_physics_process"])

	# External edit to _flowblocks_on_ready only; other functions unchanged.
	var new_source := "\n".join([
		"func _flowblocks_on_ready() -> void:",
		"\tprint('edited externally')",
		"func _flowblocks_on_physics_process(delta) -> void:",
		"\tmove_and_slide()",
		"func untouched_method() -> void:",
		"\tpass",
	])
	var changes := ScriptSyncChangeDetector.detect_changes(
		new_source,
		block_script,
		["untouched_method"],
		["_flowblocks_on_ready", "_flowblocks_on_physics_process"],
	)

	assert_true(changes["changes_detected"])
	assert_eq(changes["summary"]["changed_count"], 1)
	assert_eq(changes["summary"]["unchanged_count"], 2)

	assert_eq(changes["functions"]["_flowblocks_on_ready"]["status"], ScriptSyncChangeDetector.STATUS_CHANGED)
	assert_eq(changes["functions"]["_flowblocks_on_physics_process"]["status"], ScriptSyncChangeDetector.STATUS_UNCHANGED)
	assert_eq(changes["functions"]["untouched_method"]["status"], ScriptSyncChangeDetector.STATUS_UNCHANGED)


func test_replace_baselines_after_sync() -> void:
	var source := "\n".join([
		"func _flowblocks_on_ready() -> void:",
		"\tprint('ready')",
	])
	var block_script := _make_block_script_with_baselines(source, [], ["_flowblocks_on_ready"])
	assert_eq(block_script.managed_function_baselines.size(), 1)

	# Simulate external edit + successful import to new source.
	var new_source := "\n".join([
		"func _flowblocks_on_ready() -> void:",
		"\tprint('imported')",
	])
	var new_baselines := ScriptSyncChangeDetector.extract_baselines(new_source, [], ["_flowblocks_on_ready"])
	ScriptSyncChangeDetector.replace_baselines(block_script, new_baselines)

	# Now detect changes against the new baselines: should be unchanged.
	var changes := ScriptSyncChangeDetector.detect_changes(new_source, block_script, [], ["_flowblocks_on_ready"])
	assert_false(changes["changes_detected"])
	assert_eq(changes["summary"]["unchanged_count"], 1)


func test_detect_changes_does_not_require_explicit_managed_names_when_baselines_exist() -> void:
	var old_source := "\n".join([
		"func _flowblocks_on_ready() -> void:",
		"\tprint('ready')",
		"func unused_method() -> void:",
		"\tpass",
	])
	var block_script := _make_block_script_with_baselines(old_source, ["unused_method"], ["_flowblocks_on_ready"])

	# Change _flowblocks_on_ready; pass no managed names, only baselines used.
	var new_source := "\n".join([
		"func _flowblocks_on_ready() -> void:",
		"\tprint('edited')",
		"func unused_method() -> void:",
		"\tpass",
	])
	# Note: unused_method is managed via baseline, so it should still be detected.
	var changes := ScriptSyncChangeDetector.detect_changes(new_source, block_script)
	assert_true(changes["changes_detected"])
	assert_eq(changes["summary"]["changed_count"], 1)
	assert_eq(changes["functions"]["_flowblocks_on_ready"]["status"], ScriptSyncChangeDetector.STATUS_CHANGED)
	assert_eq(changes["functions"]["unused_method"]["status"], ScriptSyncChangeDetector.STATUS_UNCHANGED)


func test_detect_changes_non_function_code_is_not_treated_as_function() -> void:
	# Functions without managed classification should not appear as managed
	# functions and thus should not be reported as changed/new/removed.
	var source := "\n".join([
		"extends Node",
		"var health = 100",
		"",
		"func _flowblocks_on_ready() -> void:",
		"\tprint('ready')",
	])
	var block_script := _make_block_script_with_baselines(source, [], ["_flowblocks_on_ready"])

	# Change a non-function line and add a new non-managed function.
	var new_source := "\n".join([
		"extends Node",
		"var health = 200",
		"",
		"func _flowblocks_on_ready() -> void:",
		"\tprint('ready')",
		"func not_managed() -> void:",
		"\tpass",
	])
	var changes := ScriptSyncChangeDetector.detect_changes(new_source, block_script, [], ["_flowblocks_on_ready"])

	assert_false(changes["changes_detected"])
	assert_eq(changes["summary"]["unchanged_count"], 1)
	assert_eq(changes["summary"]["changed_count"], 0)
