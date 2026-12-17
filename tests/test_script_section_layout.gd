extends GutTest

const Layout = preload("res://addons/block_code/script_sync/script_section_layout.gd")
const PreservedCodeRegion = preload("res://addons/block_code/script_sync/preserved_code_region.gd")
const Splitter = preload("res://addons/block_code/script_sync/managed_function_splitter.gd")
const Identity = preload("res://addons/block_code/script_coexistence/generated_script_identity.gd")


func _sections() -> Array:
	return [
		{"id": "extends", "text": "extends Node2D"},
		{"id": "variable:a", "text": "var a: int"},
		{"id": "wrapper:_ready", "text": "func _ready():\n\tpass"},
		{"id": "signal_setup", "text": "func _flowblocks_connect_signals():\n\tpass"},
		{"id": "hook:_flowblocks_on_ready", "text": "func _flowblocks_on_ready():\n\tpass"},
		{"id": "method:m", "text": "func m():\n\tpass"},
	]


func _ids() -> Array:
	var result: Array = []
	for section in _sections():
		result.append(section["id"])
	return result


func test_section_id_helpers_match_phase4b_splitter() -> void:
	var body := (
		"extends Node2D\n\n"
		+ "var speed: int\n\n"
		+ "func _ready() -> void:\n\tpass\n\n"
		+ "func _process(delta) -> void:\n\tpass\n\n"
		+ "func _physics_process(delta) -> void:\n\tpass\n\n"
		+ "func _flowblocks_connect_signals() -> void:\n\tpass\n\n"
		+ "func _flowblocks_on_ready() -> void:\n\tpass\n\n"
		+ "func _flowblocks_on_process(delta) -> void:\n\tpass\n\n"
		+ "func _flowblocks_on_physics_process(delta) -> void:\n\tpass\n\n"
		+ "func _flowblocks_on_body_entered(body) -> void:\n\tpass\n\n"
		+ "func custom_action() -> void:\n\tpass\n"
	)
	var source := Identity.make_source(body, "res://scene.tscn::Player")
	var split := Splitter.split(source, {
		"managed_variables": ["speed"],
		"managed_hook_names": [
			"_flowblocks_on_ready",
			"_flowblocks_on_process",
			"_flowblocks_on_physics_process",
			"_flowblocks_on_body_entered",
		],
		"managed_function_names": ["custom_action"],
	})
	var ids: Array = []
	for segment in split["ordered_segments"]:
		var section_id := str(segment.get("section_id", ""))
		if not section_id.is_empty():
			ids.append(section_id)
	assert_eq(ids, [
		"header",
		"extends",
		"variable:speed",
		"wrapper:_ready",
		"wrapper:_process",
		"wrapper:_physics_process",
		"signal_setup",
		"hook:_flowblocks_on_ready",
		"hook:_flowblocks_on_process",
		"hook:_flowblocks_on_physics_process",
		"hook:_flowblocks_on_body_entered",
		"method:custom_action",
	])
	assert_eq(Layout.variable_section_id("speed"), "variable:speed")
	assert_eq(Layout.wrapper_section_id("_ready"), "wrapper:_ready")
	assert_eq(Layout.hook_section_id("_flowblocks_on_ready"), "hook:_flowblocks_on_ready")
	assert_eq(Layout.method_section_id("custom_action"), "method:custom_action")


func test_merge_sections_matches_existing_golden_spacing() -> void:
	var sections: Array = [
		{"id": "extends", "text": "extends Node2D"},
		{"id": "variable:a", "text": "var a: int"},
		{"id": "variable:b", "text": "var b: float"},
		{"id": "wrapper:_ready", "text": "func _ready() -> void:\n\tpass"},
	]
	assert_eq(
		Layout.merge_sections(sections),
		"extends Node2D\n\nvar a: int\nvar b: float\n\nfunc _ready() -> void:\n\tpass"
	)


func test_preserved_region_duplicate_keeps_all_fields() -> void:
	var original := PreservedCodeRegion.new("func kept():\n\tpass", "extends", "wrapper:_ready", 3)
	var copy = original.duplicate_region()
	assert_not_null(copy)
	assert_eq(copy.source, original.source)
	assert_eq(copy.previous_section_id, original.previous_section_id)
	assert_eq(copy.next_section_id, original.next_section_id)
	assert_eq(copy.order, original.order)


func test_remove_one_terminal_line_ending_never_trims_content() -> void:
	assert_eq(Layout.remove_one_terminal_line_ending("abc\r\n"), "abc")
	assert_eq(Layout.remove_one_terminal_line_ending("abc\n"), "abc")
	assert_eq(Layout.remove_one_terminal_line_ending("abc\r"), "abc")
	assert_eq(Layout.remove_one_terminal_line_ending("abc \n"), "abc ")
	assert_eq(Layout.remove_one_terminal_line_ending("abc\n\n"), "abc\n")
	assert_eq(Layout.remove_one_terminal_line_ending("abc"), "abc")


func test_anchor_placement_rules() -> void:
	var ids := _ids()
	var cases := [
		[PreservedCodeRegion.new("both", "extends", "wrapper:_ready", 0), 1],
		[PreservedCodeRegion.new("reversed", "hook:_flowblocks_on_ready", "extends", 0), 5],
		[PreservedCodeRegion.new("only_prev", "variable:a", "", 0), 2],
		[PreservedCodeRegion.new("only_next", "", "signal_setup", 0), 3],
		[PreservedCodeRegion.new("neither", "", "", 0), 6],
		[PreservedCodeRegion.new("header_prev", "header", "extends", 0), 0],
		[PreservedCodeRegion.new("header_next", "", "header", 0), 6],
		[PreservedCodeRegion.new("unknown_prev", "missing", "signal_setup", 0), 3],
		[PreservedCodeRegion.new("unknown_both", "missing", "also_missing", 0), 6],
	]
	for item in cases:
		var region: PreservedCodeRegion = item[0]
		assert_eq(Layout.preferred_slot(region, ids), int(item[1]), region.source)


func test_preserved_regions_never_reverse_order_on_conflicting_anchors() -> void:
	var sections := _sections()
	var region_a := PreservedCodeRegion.new(
		"func region_a() -> void:\n\tpass", "hook:_flowblocks_on_ready", "", 0
	)
	var region_b := PreservedCodeRegion.new(
		"func region_b() -> void:\n\tpass", "variable:a", "", 1
	)
	var placements := Layout.resolved_placements(_ids(), [region_a, region_b])
	assert_eq(placements.size(), 2)
	assert_eq(int(placements[0]["slot"]), 5)
	assert_eq(int(placements[1]["slot"]), 5)

	var merged := Layout.merge_sections(sections, [region_a, region_b])
	var pos_a := merged.find("func region_a()")
	var pos_b := merged.find("func region_b()")
	assert_true(pos_a >= 0)
	assert_true(pos_b >= 0)
	assert_lt(pos_a, pos_b)
	assert_false(merged.contains("\n\n\n"))


func test_conflict_chains_are_resolved_deterministically() -> void:
	var ids := _ids()
	var chain_a := PreservedCodeRegion.new("a", "hook:_flowblocks_on_ready", "", 0)
	var chain_b := PreservedCodeRegion.new("b", "variable:a", "", 1)
	var chain_c := PreservedCodeRegion.new("c", "hook:_flowblocks_on_ready", "", 2)
	var chain := Layout.resolved_placements(ids, [chain_a, chain_b, chain_c])
	assert_eq(int(chain[0]["slot"]), 5)
	assert_eq(int(chain[1]["slot"]), 5)
	assert_eq(int(chain[2]["slot"]), 5)

	var mixed_a := PreservedCodeRegion.new("a", "extends", "", 0)
	var mixed_b := PreservedCodeRegion.new("b", "wrapper:_ready", "", 1)
	var mixed_c := PreservedCodeRegion.new("c", "variable:a", "", 2)
	var mixed := Layout.resolved_placements(ids, [mixed_a, mixed_b, mixed_c])
	assert_eq(int(mixed[0]["slot"]), 1)
	assert_eq(int(mixed[1]["slot"]), 3)
	assert_eq(int(mixed[2]["slot"]), 3)


func test_same_slot_order_uses_order_then_array_index_and_skips_empty() -> void:
	var sections := _sections()
	var first := PreservedCodeRegion.new("first", "extends", "", 1)
	var second := PreservedCodeRegion.new("second", "extends", "", 0)
	var third := PreservedCodeRegion.new("third", "extends", "", 0)
	var empty := PreservedCodeRegion.new("", "extends", "", 0)
	var merged := Layout.merge_sections(sections, [first, second, third, empty])
	assert_true(merged.find("second") < merged.find("third"))
	assert_true(merged.find("third") < merged.find("first"))
	assert_false(merged.contains("\n\n\n"))


func test_preserved_source_keeps_internal_blank_lines_and_crlf() -> void:
	var sections: Array = [
		{"id": "extends", "text": "extends Node2D"},
		{"id": "wrapper:_ready", "text": "func _ready() -> void:\n\tpass"},
	]
	var region := PreservedCodeRegion.new(
		"# comment\r\n\r\nfunc custom() -> void:\r\n\tpass",
		"extends",
		"wrapper:_ready",
		0
	)
	var merged := Layout.merge_sections(sections, [region])
	assert_eq(
		merged,
		"extends Node2D\n\n# comment\r\n\r\nfunc custom() -> void:\r\n\tpass\n\nfunc _ready() -> void:\n\tpass"
	)
