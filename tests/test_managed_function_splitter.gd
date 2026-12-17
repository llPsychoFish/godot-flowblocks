extends GutTest

const Splitter = preload("res://addons/block_code/script_sync/managed_function_splitter.gd")
const Fixtures = preload("res://tests/support/phase4b_fixtures.gd")


func _segment_index_by_name(segments: Array, name: String) -> int:
	for index in range(segments.size()):
		if str(segments[index].get("name", "")) == name:
			return index
	return -1


func _find_unmanaged_containing(regions: Array, text: String) -> Dictionary:
	for region in regions:
		if str(region["raw_text"]).contains(text):
			return region
	return {}


func test_splits_header_scaffolding_managed_and_unmanaged_regions() -> void:
	var source := Fixtures.custom_unmanaged_generated_source()
	var result: Dictionary = Splitter.split(source, {
		"managed_hook_names": ["_flowblocks_on_ready"],
	})
	assert_true(result["errors"].is_empty(), str(result["errors"]))
	assert_true(result["header_present"])
	assert_eq(result["header"]["valid"], true)
	assert_true(result["header_end_offset"] > 0)
	assert_eq(result["managed_functions"].size(), 1)
	assert_eq(result["managed_functions"][0]["name"], "_flowblocks_on_ready")

	var segments: Array = result["ordered_segments"]
	var extends_index := _segment_index_by_name(segments, "extends")
	var wrapper_index := _segment_index_by_name(segments, "_ready")
	var custom_index := _segment_index_by_name(segments, "custom_helper")
	var hook_index := _segment_index_by_name(segments, "_flowblocks_on_ready")
	assert_true(extends_index >= 0)
	assert_true(wrapper_index > extends_index)
	assert_true(custom_index > wrapper_index)
	assert_true(hook_index > custom_index)
	assert_eq(segments[extends_index]["kind"], "scaffolding")
	assert_eq(segments[wrapper_index]["role"], "scaffolding")
	assert_eq(segments[wrapper_index]["section_id"], "wrapper:_ready")
	assert_eq(segments[custom_index]["kind"], "unmanaged")
	assert_eq(segments[hook_index]["kind"], "managed_function")
	assert_eq(segments[hook_index]["section_id"], "hook:_flowblocks_on_ready")

	var custom_region := _find_unmanaged_containing(result["unmanaged_regions"], "func custom_helper")
	assert_false(custom_region.is_empty())
	assert_eq(custom_region["previous_section_id"], "wrapper:_ready")
	assert_eq(custom_region["next_section_id"], "hook:_flowblocks_on_ready")
	assert_true(custom_region["raw_text"].contains("print(\"Custom code\")"))

	var health_region := _find_unmanaged_containing(result["unmanaged_regions"], "var health = 100")
	assert_false(health_region.is_empty())
	assert_eq(health_region["previous_section_id"], "extends")
	assert_eq(health_region["next_section_id"], "wrapper:_ready")


func test_classifies_wrappers_signal_setup_hooks_and_managed_methods() -> void:
	var source := Fixtures.visual_variables_and_managed_methods_source()
	var result: Dictionary = Splitter.split(source, {
		"managed_variables": ["health"],
		"managed_hook_names": ["_flowblocks_on_ready"],
		"managed_function_names": ["custom_action"],
	})
	assert_true(result["errors"].is_empty(), str(result["errors"]))

	var segments: Array = result["ordered_segments"]
	var health_index := _segment_index_by_name(segments, "health")
	assert_true(health_index >= 0)
	assert_eq(segments[health_index]["kind"], "scaffolding")
	assert_eq(segments[health_index]["section_id"], "variable:health")

	var score_index := _segment_index_by_name(segments, "score")
	assert_true(score_index >= 0)
	assert_eq(segments[score_index]["kind"], "unmanaged")

	var setup_index := _segment_index_by_name(segments, "_flowblocks_connect_signals")
	assert_true(setup_index >= 0)
	assert_eq(segments[setup_index]["kind"], "scaffolding")
	assert_eq(segments[setup_index]["section_id"], "signal_setup")

	var managed_names: Array = []
	for function_segment in result["managed_functions"]:
		managed_names.append(function_segment["name"])
	assert_eq(managed_names, ["_flowblocks_on_ready", "custom_action"])
	assert_eq(result["managed_functions"][1]["section_id"], "method:custom_action")
	assert_eq(result["managed_functions"][1]["body_raw_text"], "\tprint('action')")


func test_splits_body_without_header() -> void:
	var source := Fixtures.move_with_keys_body()
	var result: Dictionary = Splitter.split(source, {
		"managed_hook_names": ["_flowblocks_on_physics_process"],
	})
	assert_false(result["header_present"])
	assert_true(result["errors"].is_empty(), str(result["errors"]))
	assert_eq(result["managed_functions"].size(), 1)
	var function_segment: Dictionary = result["managed_functions"][0]
	assert_eq(function_segment["name"], "_flowblocks_on_physics_process")
	assert_true(function_segment["body_raw_text"].contains("var dir = Vector2()"))
	assert_true(function_segment["body_raw_text"].contains("move_and_slide()"))


func test_merges_adjacent_unmanaged_regions_with_internal_blank_lines() -> void:
	var source := "\n".join([
		"var a = 1",
		"",
		"var b = 2",
		"",
		"func custom():",
		"\tpass",
		"",
	])
	var result: Dictionary = Splitter.split(source, {})
	assert_true(result["errors"].is_empty(), str(result["errors"]))
	assert_eq(result["unmanaged_regions"].size(), 1)
	var region: Dictionary = result["unmanaged_regions"][0]
	assert_eq(region["raw_text"], source)
	assert_eq(region["previous_section_id"], "")
	assert_eq(region["next_section_id"], "")


func test_only_supplied_hook_names_are_managed() -> void:
	var source := "\n".join([
		"func _flowblocks_on_ready() -> void:",
		"\tpass",
		"",
		"func _flowblocks_on_body_entered(body: Node2D) -> void:",
		"\tpass",
		"",
		"func _flowblocks_on_custom_helper() -> void:",
		"\tprint('custom')",
		"",
	])
	var result: Dictionary = Splitter.split(source, {
		"managed_hook_names": [
			"_flowblocks_on_ready",
			"_flowblocks_on_body_entered",
		],
	})
	assert_true(result["errors"].is_empty(), str(result["errors"]))
	var managed_names: Array = []
	for function_segment in result["managed_functions"]:
		managed_names.append(function_segment["name"])
	assert_eq(managed_names, ["_flowblocks_on_ready", "_flowblocks_on_body_entered"])
	for function_segment in result["managed_functions"]:
		assert_eq(function_segment["label"], "hook")
		assert_eq(function_segment["section_id"], "hook:%s" % function_segment["name"])

	var custom_segment: Dictionary = {}
	for segment in result["ordered_segments"]:
		if segment.get("name", "") == "_flowblocks_on_custom_helper":
			custom_segment = segment
	assert_false(custom_segment.is_empty())
	assert_eq(custom_segment["kind"], "unmanaged")
	assert_eq(custom_segment["role"], "unmanaged")
	var custom_region := _find_unmanaged_containing(
		result["unmanaged_regions"], "func _flowblocks_on_custom_helper"
	)
	assert_false(custom_region.is_empty())
	assert_true(custom_region["raw_text"].contains("print('custom')"))


func test_prefixed_function_stays_unmanaged_without_hook_supply() -> void:
	var source := "\n".join([
		"func _flowblocks_on_ready() -> void:",
		"\tpass",
		"",
		"func _flowblocks_on_user_helper() -> void:",
		"\tpass",
		"",
	])
	var result: Dictionary = Splitter.split(source, {})
	assert_true(result["managed_functions"].is_empty())
	assert_eq(result["unmanaged_regions"].size(), 1)
	assert_true(result["unmanaged_regions"][0]["raw_text"].contains("_flowblocks_on_user_helper"))


func test_invalid_header_is_reported() -> void:
	var source := "\n".join([
		"# @flowblocks-generated v1",
		"# @flowblocks-source: test",
		"# @flowblocks-body-sha256: not-a-hash",
		"# @flowblocks-header-sha256: not-a-hash",
		"",
		"extends Node",
		"",
	])
	var result: Dictionary = Splitter.split(source, {})
	assert_true(result["header_present"])
	var found := false
	for error in result["errors"]:
		if error.get("code", "") == "invalid_header":
			found = true
	assert_true(found, str(result["errors"]))


func test_all_fixtures_split_without_parser_errors() -> void:
	for fixture in Fixtures.all_fixtures():
		var result: Dictionary = Splitter.split(fixture["source"], {})
		assert_true(result["errors"].is_empty(), "%s: %s" % [fixture["name"], str(result["errors"])])
		assert_true(result["ordered_segments"].size() > 0, fixture["name"])
